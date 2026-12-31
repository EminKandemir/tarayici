"""Settings file `ayar.json` next to the program: pairing code, port,
COLMAP path, output root.  The pairing code is generated once."""
from __future__ import annotations

import json
import os
import re
import secrets

KLASOR = os.path.dirname(os.path.abspath(__file__))
VARSAYILAN_YOL = os.path.join(KLASOR, "ayar.json")
VARSAYILAN = {
    "kod": None,
    "port": 8765,
    "colmap": os.path.join(KLASOR, "tools", "colmap", "bin", "colmap.exe"),
    "cikti_koku": "E:/Taramalar",
}


def yeni_kod() -> str:
    return f"{secrets.randbelow(10 ** 6):06d}"


def yukle(yol: str = VARSAYILAN_YOL) -> dict:
    """Read the settings, filling in defaults; create the file (with a new
    code) when it does not exist.  A file that cannot be read as JSON is an
    error: it is not replaced silently, because that would change the code."""
    ayar = dict(VARSAYILAN)
    degisti = True
    if os.path.exists(yol):
        try:
            with open(yol, encoding="utf-8") as f:
                okunan = json.load(f)
        except (OSError, ValueError) as hata:
            raise RuntimeError(f"Ayar dosyası okunamadı: {yol} ({hata})") from hata
        if not isinstance(okunan, dict):
            raise RuntimeError(f"Ayar dosyası bozuk: {yol}")
        degisti = any(k not in okunan for k in VARSAYILAN)
        ayar.update({k: v for k, v in okunan.items() if k in VARSAYILAN and v is not None})
    if not isinstance(ayar["kod"], str) or not re.fullmatch(r"\d{6}", ayar["kod"]):
        ayar["kod"], degisti = yeni_kod(), True
    if isinstance(ayar["port"], bool) or not isinstance(ayar["port"], int) or not 1 <= ayar["port"] <= 65535:
        ayar["port"], degisti = VARSAYILAN["port"], True
    if degisti:
        kaydet(ayar, yol)
    return ayar


def kaydet(ayar: dict, yol: str = VARSAYILAN_YOL) -> None:
    gecici = yol + ".yeni"
    with open(gecici, "w", encoding="utf-8") as f:
        json.dump(ayar, f, indent=2, ensure_ascii=False)
    os.replace(gecici, yol)
