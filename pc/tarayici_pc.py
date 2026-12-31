"""Tarayıcı PC: receives photos from the phone app over the local network,
runs COLMAP, scales the model with the printed AprilTag markers and writes
the result for CAD.  Start with baslat.bat or:  py -3.13 tarayici_pc.py
"""
from __future__ import annotations

import argparse
import logging
import os
import socket
import sys

import ayarlar


def yerel_adresler() -> list:
    """IPv4 addresses of this PC on the local network (no packets are sent)."""
    adresler = []
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        try:
            s.connect(("192.0.2.1", 9))      # documentation address; UDP connect sends nothing
            adresler.append(s.getsockname()[0])
        finally:
            s.close()
    except OSError:
        pass
    try:
        for bilgi in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
            adresler.append(bilgi[4][0])
    except OSError:
        pass
    temiz = []
    for a in adresler:
        if a not in temiz and not a.startswith(("127.", "169.254.", "0.")):
            temiz.append(a)
    return temiz


def afis(ayar: dict, host: str, port: int) -> str:
    """The start banner: the only place where the pairing code is shown."""
    adresler = yerel_adresler() if host in ("0.0.0.0", "") else [host]
    satirlar = ["", "=" * 58, "  TARAYICI PC çalışıyor", "=" * 58, "",
                "  Telefondaki uygulamada \"PC'ye gönder\" ayarına şunları yazın:", ""]
    if adresler:
        satirlar += [f"    Adres : {a}" for a in adresler]
        if len(adresler) > 1:
            satirlar.append("            (birden fazlaysa telefonla aynı ağda olanı seçin)")
    else:
        satirlar.append("    Adres : bulunamadı (bu bilgisayar bir ağa bağlı mı?)")
    satirlar += [f"    Port  : {port}", f"    Kod   : {ayar['kod']}", "",
                 f"  Sonuçlar: {os.path.normpath(ayar['cikti_koku'])}",
                 "  Telefon ve bilgisayar aynı Wi-Fi ağında olmalı.",
                 "  Kapatmak için bu pencerede Ctrl+C.", ""]
    return "\n".join(satirlar)


def main(argv=None) -> int:
    for akis in (sys.stdout, sys.stderr):     # Turkish text must never crash the console
        try:
            akis.reconfigure(errors="replace")
        except (AttributeError, ValueError):
            pass
    p = argparse.ArgumentParser(description="Tarayıcı PC sunucusu")
    p.add_argument("--host", default="0.0.0.0", help="dinlenecek adres (varsayılan 0.0.0.0)")
    p.add_argument("--port", type=int, default=None, help="port (varsayılan ayar.json içindeki, 8765)")
    p.add_argument("--ayar", default=ayarlar.VARSAYILAN_YOL, help="ayar dosyası")
    a = p.parse_args(argv)
    logging.basicConfig(stream=sys.stderr, level=logging.INFO, format="%(asctime)s %(message)s",
                        datefmt="%H:%M:%S")
    try:
        ayar = ayarlar.yukle(a.ayar)
    except RuntimeError as hata:
        print(hata, file=sys.stderr)
        return 2
    port = a.port if a.port is not None else ayar["port"]
    if not os.path.isfile(ayar["colmap"]):
        print(f"UYARI: COLMAP bulunamadı: {ayar['colmap']}\n"
              "       ayar.json içindeki \"colmap\" yolunu düzeltin.", file=sys.stderr)
    from isler import IsDeposu
    from sunucu import Sunucu
    try:
        depo = IsDeposu(ayar)
        sunucu = Sunucu((a.host, port), depo, ayar["kod"])
    except OSError as hata:
        print(f"Sunucu başlatılamadı ({a.host}:{port}): {hata}", file=sys.stderr)
        return 1
    print(afis(ayar, a.host, sunucu.server_address[1]), flush=True)
    try:
        sunucu.serve_forever()
    except KeyboardInterrupt:
        print("\nKapatılıyor...", flush=True)
    finally:
        depo.kapat()
        sunucu.server_close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
