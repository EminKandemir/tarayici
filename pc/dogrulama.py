"""Validation of everything that arrives from the network, and of names
that end up in file paths."""
from __future__ import annotations

import math
import re
import unicodedata

FOTO_ADI = re.compile(r"^[A-Za-z0-9_-]{1,40}\.jpg$")
IS_KIMLIGI = re.compile(r"^[0-9a-f]{16}$")
EN_BUYUK_FOTO_BAYT = 40 * 1024 * 1024
EN_COK_FOTO = 600
EN_AZ_FOTO = 3
EN_BUYUK_JSON_BAYT = 64 * 1024
KALITELER = ("normal", "high")
EN_BUYUK_ETIKET_ID = 586          # tag36h11 has 587 codes

# Windows device names: a file called NUL.jpg or COM1.jpg is not a file.
_AYGIT_ADLARI = {"CON", "PRN", "AUX", "NUL"} | {f"COM{i}" for i in range(10)} | {f"LPT{i}" for i in range(10)}


class Gecersiz(Exception):
    """Invalid request; the message is Turkish and safe to show."""


def foto_adi_gecerli(ad: str) -> bool:
    if not isinstance(ad, str) or not FOTO_ADI.fullmatch(ad):   # fullmatch: "$" would accept a trailing newline
        return False
    return ad[:-4].upper() not in _AYGIT_ADLARI


def _sayi(deger, alan: str, alt: float, ust: float) -> float:
    if isinstance(deger, bool) or not isinstance(deger, (int, float)):
        raise Gecersiz(f"{alan} sayı olmalı")
    deger = float(deger)
    if not math.isfinite(deger) or deger < alt or deger > ust:
        raise Gecersiz(f"{alan} geçersiz")
    return deger


def _tamsayi(deger, alan: str, alt: int, ust: int) -> int:
    if isinstance(deger, bool) or not isinstance(deger, int):
        raise Gecersiz(f"{alan} tam sayı olmalı")
    if deger < alt or deger > ust:
        raise Gecersiz(f"{alan} {alt} ile {ust} arasında olmalı")
    return deger


def isaretleri_dogrula(m):
    """Validate the `markers` object; returns a clean copy (known keys only)
    or None for null."""
    if m is None:
        return None
    if not isinstance(m, dict):
        raise Gecersiz("markers nesne ya da null olmalı")
    if m.get("family") != "tag36h11":
        raise Gecersiz("İşaret ailesi desteklenmiyor (yalnızca tag36h11)")
    boy = _sayi(m.get("tag_size_mm"), "tag_size_mm", 1.0, 1000.0)
    gruplar = m.get("groups")
    if not isinstance(gruplar, list) or not 1 <= len(gruplar) <= 16:
        raise Gecersiz("groups 1 ile 16 arasında grup içermeli")
    gorulen, temiz = set(), []
    for g in gruplar:
        if not isinstance(g, dict):
            raise Gecersiz("grup nesne olmalı")
        ad = g.get("name")
        if not isinstance(ad, str) or not 1 <= len(ad) <= 40:
            raise Gecersiz("grup adı geçersiz")
        etiketler = g.get("tags")
        if not isinstance(etiketler, list) or not 1 <= len(etiketler) <= 64:
            raise Gecersiz("grup 1 ile 64 arasında işaret içermeli")
        liste = []
        for e in etiketler:
            if not isinstance(e, dict):
                raise Gecersiz("işaret nesne olmalı")
            kimlik = _tamsayi(e.get("id"), "işaret id", 0, EN_BUYUK_ETIKET_ID)
            if kimlik in gorulen:
                raise Gecersiz("aynı işaret id iki kez verilmiş")
            gorulen.add(kimlik)
            liste.append({"id": kimlik, "x": _sayi(e.get("x"), "işaret x", -1e5, 1e5),
                          "y": _sayi(e.get("y"), "işaret y", -1e5, 1e5)})
        temiz.append({"name": ad, "tags": liste})
    return {"family": "tag36h11", "tag_size_mm": boy, "groups": temiz}


def is_istegini_dogrula(veri) -> dict:
    """Validate the body of POST /jobs."""
    if not isinstance(veri, dict):
        raise Gecersiz("İstek bir JSON nesnesi olmalı")
    ad = veri.get("name")
    if not isinstance(ad, str) or not 1 <= len(ad.strip()) <= 100 or any(ord(c) < 32 for c in ad):
        raise Gecersiz("name 1 ile 100 karakter arasında bir metin olmalı")
    kalite = veri.get("quality")
    if kalite not in KALITELER:
        raise Gecersiz("quality 'normal' ya da 'high' olmalı")
    kirp = veri.get("crop", True)          # optional: an older app does not send it
    if not isinstance(kirp, bool):
        raise Gecersiz("crop true ya da false olmalı")
    return {
        "ad": ad.strip(),
        "foto_sayisi": _tamsayi(veri.get("photo_count"), "photo_count", 1, EN_COK_FOTO),
        "kalite": kalite,
        "isaretler": isaretleri_dogrula(veri.get("markers")),
        "kirp": kirp,
    }


_TR = str.maketrans("çğıöşüÇĞİÖŞÜ", "cgiosuCGIOSU")


def guvenli_ad(ad: str, en_cok: int = 40) -> str:
    """A name that is safe as a folder / file name on Windows: ASCII letters,
    digits, '_' and '-' only, never empty, never a device name."""
    ad = unicodedata.normalize("NFKD", str(ad).translate(_TR))
    ad = ad.encode("ascii", "ignore").decode("ascii")
    ad = re.sub(r"[^A-Za-z0-9_-]+", "_", ad)
    ad = re.sub(r"_+", "_", ad).strip("_-")[:en_cok].strip("_-")
    if not ad:
        return "tarama"
    if ad.upper() in _AYGIT_ADLARI:
        return "tarama_" + ad
    return ad
