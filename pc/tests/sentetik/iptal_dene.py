"""Synthetic test, extra: cancelling a running job really stops COLMAP.

  py -3.13 iptal_dene.py --ayar <ayar.json> --foto <klasor> [--port N] [--adim "Yoğun derinlik"]

Uploads the photos, starts the job, waits until the given step is running,
sends POST /cancel, then checks that the job reports `cancelled`, that no
colmap.exe process is left and that the bulky dense files are gone.
"""
from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
import time

from telefon_taklit import Telefon


def colmap_sayisi() -> int:
    cikti = subprocess.run(["tasklist", "/FI", "IMAGENAME eq colmap.exe", "/FO", "CSV", "/NH"],
                           capture_output=True, text=True).stdout
    return sum(1 for s in cikti.splitlines() if s.lower().startswith('"colmap.exe"'))


def main() -> int:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    p = argparse.ArgumentParser()
    p.add_argument("--ayar", required=True)
    p.add_argument("--foto", required=True)
    p.add_argument("--port", type=int, default=None)
    p.add_argument("--adim", default="Yoğun derinlik")
    p.add_argument("--atla", type=int, default=3)
    a = p.parse_args()
    with open(a.ayar, encoding="utf-8") as f:
        ayar = json.load(f)
    t = Telefon("127.0.0.1", a.port or ayar["port"], ayar["kod"])
    fotolar = sorted(f for f in os.listdir(a.foto) if f.endswith(".jpg"))[::a.atla]
    kimlik = t.js("POST", "/jobs", json_govde={"name": "iptal denemesi", "photo_count": len(fotolar),
                                               "quality": "normal", "markers": None})[1]["id"]
    for ad in fotolar:
        with open(os.path.join(a.foto, ad), "rb") as f:
            assert t.istek("PUT", f"/jobs/{kimlik}/photos/{ad}", f.read())[0] == 200
    assert t.js("POST", f"/jobs/{kimlik}/start")[0] == 200
    print("is:", kimlik, "foto:", len(fotolar))
    while True:
        d = t.js("GET", f"/jobs/{kimlik}")[1]
        if d["step"] == a.adim or d["status"] != "running" and d["status"] != "queued":
            break
        time.sleep(0.5)
    time.sleep(5.0)
    print("iptalden once:", d["status"], d["step"], "| colmap.exe sayisi:", colmap_sayisi())
    t0 = time.time()
    print("cancel:", t.js("POST", f"/jobs/{kimlik}/cancel"))
    while True:
        d = t.js("GET", f"/jobs/{kimlik}")[1]
        if d["status"] != "running":
            break
        time.sleep(0.2)
    print(f"iptalden sonra ({time.time() - t0:.1f} sn):", d["status"], d["step"], "|", d["message"])
    time.sleep(1.0)
    print("colmap.exe sayisi:", colmap_sayisi())
    klasor = os.path.join(ayar["cikti_koku"], "_isler", kimlik)
    print("is klasoru:", sorted(os.listdir(klasor)))
    yogun = os.path.join(klasor, "yogun")
    print("yogun/stereo duruyor mu:", os.path.exists(os.path.join(yogun, "stereo")))
    print("model istegi:", t.istek("GET", f"/jobs/{kimlik}/model")[0])
    return 0 if d["status"] == "cancelled" and colmap_sayisi() == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
