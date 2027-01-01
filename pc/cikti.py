"""The last stage of a job: from COLMAP's raw mesh and the scale result to
the files in the output folder, the preview for the phone and the report."""
from __future__ import annotations

import json
import os
import time

import numpy as np

import mesh_io
import mesh_islem
import model_hazirla
import olcek
import rapor as rapor_modulu
from colmap_kosucu import IptalEdildi
from dogrulama import guvenli_ad
from hatalar import IslemHatasi

ONIZLEME_UCGEN = 150_000
BUYUK_MODEL_UCGEN = 2_000_000


def icinde(yol: str, kok: str) -> bool:
    """True when `yol` is strictly inside the folder `kok`."""
    yol, kok = os.path.realpath(yol), os.path.realpath(kok)
    return yol != kok and os.path.commonpath([yol, kok]) == kok


def _cikti_klasoru(kok: str, ad: str) -> str:
    os.makedirs(kok, exist_ok=True)
    taban = f"{guvenli_ad(ad)}_{time.strftime('%Y-%m-%d_%H%M')}"
    for ek in [""] + [f"_{i}" for i in range(2, 100)]:
        yol = os.path.join(kok, taban + ek)
        if not icinde(yol, kok):
            raise IslemHatasi("Çıktı klasörü oluşturulamadı.")
        try:
            os.mkdir(yol)
            return yol
        except FileExistsError:
            continue
    raise IslemHatasi("Çıktı klasörü oluşturulamadı.")


def sonuclandir(ham_mesh: str, sonuc: olcek.OlcekSonucu, *, ad: str, kalite: str, cikti_koku: str,
                is_klasoru: str, foto_sayisi: int, hizalanan: int, uyarilar: list, t0: float,
                iz=None, iptal=None, kirp: bool = True, notlar=None) -> dict:
    """COLMAP's raw mesh + the scale result -> the output folder (STL, OBJ,
    PLY, rapor.json, rapor.txt) and the preview for the phone.
    Returns {"rapor": report dict, "onizleme": preview path}."""
    def oran(x):
        if iz is not None:
            iz.oran(x)

    mesh = mesh_io.ply_oku(ham_mesh)
    if len(mesh.f) == 0:
        raise IslemHatasi("Yüzey oluşturulamadı (model boş).")
    v, f, renk, bilgi = model_hazirla.hazirla(mesh, sonuc, kirp)
    del mesh
    uyarilar = list(uyarilar) + list(sonuc.uyarilar) + bilgi["uyarilar"]
    if len(f) > BUYUK_MODEL_UCGEN:
        uyarilar.append(f"Model çok ayrıntılı ({len(f)} üçgen); CAD programı yavaş açabilir.")
    oran(0.2)
    if iptal is not None and iptal.is_set():      # last point where a cancel still leaves no output
        raise IptalEdildi()
    cikti = _cikti_klasoru(cikti_koku, ad)
    # File names say whether the numbers are millimetres.
    kok = guvenli_ad(ad) + ("_mm" if sonuc.olcekli else "_olceksiz")
    birim = "mm, Z yukari" if sonuc.sayfa_cercevesi else ("mm" if sonuc.olcekli else "olceksiz (COLMAP birimi)")
    mesh_io.stl_yaz(os.path.join(cikti, kok + ".stl"), v, f, "Tarayici PC - birim: " + birim)
    oran(0.4)
    mesh_io.obj_yaz(os.path.join(cikti, kok + ".obj"), v, f, "Tarayici PC\nbirim: " + birim)
    oran(0.7)
    mesh_io.ply_yaz(os.path.join(cikti, kok + ".ply"), v, f, renk, "Tarayici PC, birim: " + birim)
    # Preview for the phone: at most 150 000 triangles; metres with Y up
    # when scaled, COLMAP units unchanged when not.
    ov, of = mesh_islem.kucult(v, f, ONIZLEME_UCGEN)
    onizleme = os.path.join(is_klasoru, "onizleme.obj")
    mesh_io.obj_yaz(onizleme, mesh_islem.onizleme_noktalari(ov) if sonuc.olcekli else ov, of, None, 6)
    oran(0.9)
    sureler = []
    if iz is not None:
        iz.bitir()
        sureler = iz.sureler
    boyut = (v.max(axis=0) - v.min(axis=0)) if len(v) else np.zeros(3)
    dosyalar = [kok + ".stl", kok + ".obj", kok + ".ply", "rapor.json", "rapor.txt"]
    rapor = rapor_modulu.json_temizle({
        "scaled": sonuc.olcekli, "scale_source": sonuc.kaynak, "tags_seen": sonuc.gorulen,
        "fit_rms_mm": sonuc.uyum_rms_mm, "check_max_mm": sonuc.kontrol_en_buyuk_mm,
        "check_rms_mm": sonuc.kontrol_rms_mm, "check_count": len(sonuc.kontrol_hatalari_mm),
        "photos_total": foto_sayisi, "photos_registered": hizalanan,
        "triangles": len(f), "preview_triangles": len(of), "size_mm": boyut,
        "output_folder": os.path.normpath(cikti), "files": dosyalar,
        "seconds": round(time.time() - t0, 1), "warnings": uyarilar,
        "cropped": bilgi["kirpildi"], "notes": list(notlar or []),
    })
    kirpma = None
    if bilgi["kirpildi"]:
        taban = f"{model_hazirla.KIRP_TABAN_MM:g}".replace(".", ",")
        kirpma = (f"sayfa, masa ve arka plan kesildi (sayfanın {taban} mm "
                  "üstünden; kesim kenarı sayfa düzlemine indirildi). Modelin altı açıktır.")
        if bilgi["atilan_parca"]:
            kirpma += f" {bilgi['atilan_parca']} küçük kopuk parça atıldı."
    with open(os.path.join(cikti, "rapor.json"), "w", encoding="utf-8") as dosya:
        json.dump(rapor, dosya, indent=2, ensure_ascii=False, allow_nan=False)
    with open(os.path.join(cikti, "rapor.txt"), "w", encoding="utf-8-sig") as dosya:
        dosya.write(rapor_modulu.metin_olustur(rapor, ad, kalite, kirpma, sureler))
    return {"rapor": rapor, "onizleme": onizleme}
