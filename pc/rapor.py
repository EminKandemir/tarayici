"""The report: the JSON object for the phone and the Turkish text file."""
from __future__ import annotations

import math
import time

import numpy as np


def json_temizle(o):
    """Make an object safe for strict JSON: numpy types become Python types
    and NaN / infinity become null."""
    if isinstance(o, dict):
        return {str(k): json_temizle(v) for k, v in o.items()}
    if isinstance(o, (list, tuple)):
        return [json_temizle(v) for v in o]
    if isinstance(o, np.ndarray):
        return json_temizle(o.tolist())
    if isinstance(o, (bool, np.bool_)):
        return bool(o)
    if isinstance(o, (int, np.integer)):
        return int(o)
    if isinstance(o, (float, np.floating)):
        return float(o) if math.isfinite(float(o)) else None
    return o


def _tr(sayi, ondalik: int = 2) -> str:
    """Number with a decimal comma, as written in Turkish."""
    if sayi is None:
        return "-"
    return f"{sayi:.{ondalik}f}".replace(".", ",")


def metin_olustur(rapor: dict, ad: str, kalite: str, kirpma: str | None, sureler: list) -> str:
    r = rapor
    s = ["TARAMA RAPORU", "=============", "",
         f"Ad      : {ad}",
         f"Tarih   : {time.strftime('%Y-%m-%d %H:%M')}",
         f"Kalite  : {'yüksek' if kalite == 'high' else 'normal'}",
         f"Fotoğraf: {r['photos_total']} gönderildi, {r['photos_registered']} tanesi hizalandı", ""]
    s.append("ÖLÇEK")
    if r["scaled"]:
        kaynak = "A4 işaret sayfasından" if r["scale_source"] == "sayfa" else "ölçü şeritlerinden"
        s.append(f"  Model GERÇEK ÖLÇÜDE (milimetre). Ölçek {kaynak} alındı.")
        s.append("  Görülen işaretler: " + ", ".join(str(i) for i in r["tags_seen"]))
        if r["fit_rms_mm"] is not None:
            s.append(f"  Uyum hatası (RMS): {_tr(r['fit_rms_mm'], 3)} mm")
        if r["check_count"]:
            s.append(f"  Bağımsız kontrol : {r['check_count']} ölçüm, en büyük hata "
                     f"{_tr(r['check_max_mm'], 3)} mm, ortalama (RMS) {_tr(r['check_rms_mm'], 3)} mm")
        else:
            s.append("  Bağımsız kontrol : yapılamadı (yeterli işaret yok)")
    else:
        s.append("  Model ÖLÇEKSİZ. İşaretler görülmediği için boyutlar milimetre DEĞİLDİR;")
        s.append("  dosya adlarında _olceksiz yazar. CAD'de kullanmadan önce elle ölçeklemek gerekir.")
    s += ["", "BU SAYILAR NE DEMEK?",
          "  Uyum hatası: işaretlerin bilinen yerleri ile modelde ölçülen yerleri arasındaki",
          "  ortalama fark. Küçük olması (0,2 mm altı) işaretlerin doğru bulunduğunu gösterir.",
          "  Bağımsız kontrol: her işaret sırayla hesap dışında bırakılıp yeri diğerlerinden",
          "  tahmin edilir; şerit varsa şeridin bilinen boyu modelde ölçülenle karşılaştırılır.",
          "  En büyük hata, modelde bir cetvel ölçüsünün işaretler arasında en çok ne kadar",
          "  şaşabileceğini gösterir. Bu sayılar ölçeğin doğruluğudur; nesne yüzeyindeki ince",
          "  ayrıntının hatası fotoğraf kalitesine bağlıdır ve bundan büyük olabilir.", ""]
    s.append("MODEL")
    b = r["size_mm"]
    birim = "mm" if r["scaled"] else "birim (ölçeksiz)"
    s.append(f"  Boyut (X x Y x Z): {_tr(b[0], 1)} x {_tr(b[1], 1)} x {_tr(b[2], 1)} {birim}")
    s.append(f"  Üçgen sayısı     : {r['triangles']} (telefon önizlemesi: {r['preview_triangles']})")
    if r["scale_source"] == "sayfa":
        s.append("  Eksenler         : X sayfanın sağı, Y sayfanın yukarısı, Z yukarı;")
        s.append("                     başlangıç noktası sayfanın ortası, sayfa düzlemi Z = 0.")
    if kirpma:
        s.append("  Kırpma           : " + kirpma)
    s += ["", "DOSYALAR", f"  Klasör: {r['output_folder']}"]
    s += [f"    {d}" for d in r["files"]]
    s.append("  STL: 3B yazıcı ve CAD için; OBJ ve PLY: aynı model, başka programlar için.")
    if r.get("notes"):
        s += ["", "İŞLEM NOTLARI"] + [f"  - {n}" for n in r["notes"]]
    if r["warnings"]:
        s += ["", "UYARILAR"] + [f"  - {u}" for u in r["warnings"]]
    s += ["", "SÜRELER"] + [f"  {ad_:<18}: {_tr(sn, 1)} sn" for ad_, sn in sureler]
    s.append(f"  {'Toplam':<18}: {_tr(r['seconds'], 1)} sn")
    return "\n".join(s) + "\n"
