"""Jobs: storage on disk, upload bookkeeping, the single worker that runs
one job at a time."""
from __future__ import annotations

import json
import logging
import os
import queue
import secrets
import threading
import traceback

import dogrulama
from colmap_kosucu import ColmapHatasi, IptalEdildi, Kosucu
from hatalar import IslemHatasi

gunluk = logging.getLogger("tarayici")
EN_COK_ACIK_IS = 20
JPEG_BASI = b"\xff\xd8\xff"


class Cakisma(Exception):
    """The request does not fit the job's state (HTTP 409)."""


class Is:
    def __init__(self, kimlik: str, klasor: str, istek: dict):
        self.kimlik, self.klasor = kimlik, klasor
        self.ad, self.foto_sayisi = istek["ad"], istek["foto_sayisi"]
        self.kalite, self.isaretler = istek["kalite"], istek["isaretler"]
        self.kirp = bool(istek.get("kirp", True))
        self.durum, self.adim, self.ilerleme, self.mesaj = "uploading", "Yükleme", 0.0, ""
        self.rapor = None
        self.onizleme: str | None = None
        self.fotolar: set = set()          # lower-cased file names
        self.kosucu: Kosucu | None = None
        self.kilit = threading.Lock()

    @property
    def foto_klasoru(self) -> str:
        return os.path.join(self.klasor, "foto")

    def durum_sozlugu(self) -> dict:
        with self.kilit:
            return {"status": self.durum, "step": self.adim, "progress": round(self.ilerleme, 4),
                    "message": self.mesaj, "report": self.rapor}

    def kaydet(self) -> None:
        """Write the job's state next to its photos (read again at start-up)."""
        with self.kilit:
            veri = {"id": self.kimlik, "ad": self.ad, "foto_sayisi": self.foto_sayisi,
                    "kalite": self.kalite, "isaretler": self.isaretler, "kirp": self.kirp,
                    "durum": self.durum,
                    "adim": self.adim, "ilerleme": self.ilerleme, "mesaj": self.mesaj, "rapor": self.rapor}
        gecici = os.path.join(self.klasor, "is.json.yeni")
        try:
            with open(gecici, "w", encoding="utf-8") as f:
                json.dump(veri, f, ensure_ascii=False)
            os.replace(gecici, os.path.join(self.klasor, "is.json"))
        except OSError:
            gunluk.warning("iş durumu yazılamadı: %s", self.kimlik)


class IsDeposu:
    def __init__(self, ayar: dict, boru=None):
        self.ayar = ayar
        self.kok = os.path.join(os.path.normpath(ayar["cikti_koku"]), "_isler")
        os.makedirs(self.kok, exist_ok=True)
        self._boru = boru
        self._isler: dict = {}
        self._kilit = threading.Lock()
        self._kuyruk: queue.Queue = queue.Queue()
        self._eskileri_yukle()
        self._isci = threading.Thread(target=self._calis, name="isci", daemon=True)
        self._isci.start()

    # ----- storage -------------------------------------------------------
    def _eskileri_yukle(self) -> None:
        """Jobs from an earlier run: finished ones stay available; jobs that
        were waiting or running when the program stopped are marked failed."""
        for ad in os.listdir(self.kok):
            klasor = os.path.join(self.kok, ad)
            if not dogrulama.IS_KIMLIGI.fullmatch(ad) or not os.path.isfile(os.path.join(klasor, "is.json")):
                continue
            try:
                with open(os.path.join(klasor, "is.json"), encoding="utf-8") as f:
                    veri = json.load(f)
                is_ = Is(ad, klasor, {"ad": str(veri["ad"]), "foto_sayisi": int(veri["foto_sayisi"]),
                                      "kalite": veri["kalite"], "isaretler": veri.get("isaretler"),
                                      "kirp": veri.get("kirp", True)})
                is_.durum, is_.adim = veri["durum"], veri.get("adim", "")
                is_.ilerleme, is_.mesaj, is_.rapor = float(veri.get("ilerleme", 0)), veri.get("mesaj", ""), veri.get("rapor")
                if os.path.isdir(is_.foto_klasoru):
                    is_.fotolar = {d.lower() for d in os.listdir(is_.foto_klasoru)
                                   if dogrulama.foto_adi_gecerli(d)}
                if is_.durum in ("queued", "running"):
                    is_.durum, is_.adim = "failed", "Hata"
                    is_.mesaj = "PC programı iş sürerken kapandı; işi telefondan yeniden gönderin."
                    is_.kaydet()
                yol = os.path.join(klasor, "onizleme.obj")
                if is_.durum == "done" and os.path.isfile(yol):
                    is_.onizleme = yol
                self._isler[ad] = is_
            except (OSError, ValueError, KeyError, TypeError):
                gunluk.warning("eski iş okunamadı: %s", ad)

    def olustur(self, istek: dict) -> Is:
        with self._kilit:
            acik = sum(1 for i in self._isler.values() if i.durum == "uploading")
            if acik >= EN_COK_ACIK_IS:
                raise Cakisma("Yüklemesi bitmemiş çok fazla iş var; birini iptal edin.")
            while True:
                kimlik = secrets.token_hex(8)      # server-generated, 16 hex chars
                if kimlik not in self._isler:
                    break
            klasor = os.path.join(self.kok, kimlik)
            os.makedirs(os.path.join(klasor, "foto"))
            os.makedirs(os.path.join(klasor, "_yukleme"))
            is_ = Is(kimlik, klasor, istek)
            self._isler[kimlik] = is_
        is_.kaydet()
        return is_

    def al(self, kimlik: str) -> Is | None:
        if not isinstance(kimlik, str) or not dogrulama.IS_KIMLIGI.fullmatch(kimlik):
            return None
        with self._kilit:
            return self._isler.get(kimlik)

    # ----- upload --------------------------------------------------------
    def _yukleme_uygun(self, is_: Is, ad: str) -> None:
        if is_.durum != "uploading":
            raise Cakisma("Bu iş için fotoğraf yükleme kapandı.")
        if ad.lower() not in is_.fotolar and len(is_.fotolar) >= dogrulama.EN_COK_FOTO:
            raise Cakisma(f"Bir işte en çok {dogrulama.EN_COK_FOTO} fotoğraf olabilir.")

    def foto_kaydet(self, is_: Is, ad: str, akis, uzunluk: int) -> int:
        """Store one photo from the stream (exactly `uzunluk` bytes).  The
        name must already be validated.  Returns the number of photos so far."""
        if not dogrulama.foto_adi_gecerli(ad):
            raise dogrulama.Gecersiz("Dosya adı geçersiz.")
        if not 0 < uzunluk <= dogrulama.EN_BUYUK_FOTO_BAYT:
            raise dogrulama.Gecersiz("Fotoğraf boyutu geçersiz.")
        with is_.kilit:
            self._yukleme_uygun(is_, ad)
        gecici = os.path.join(is_.klasor, "_yukleme", secrets.token_hex(8) + ".part")
        try:
            kalan, ilk = uzunluk, True
            with open(gecici, "wb") as f:
                while kalan > 0:
                    parca = akis.read(min(kalan, 1 << 16))
                    if not parca:
                        raise dogrulama.Gecersiz("Fotoğraf eksik geldi.")
                    if ilk and not parca.startswith(JPEG_BASI):
                        raise dogrulama.Gecersiz("Dosya JPEG değil.")
                    ilk = False
                    f.write(parca)
                    kalan -= len(parca)
            with is_.kilit:
                self._yukleme_uygun(is_, ad)      # the state may have changed meanwhile
                os.replace(gecici, os.path.join(is_.foto_klasoru, ad))
                is_.fotolar.add(ad.lower())
                return len(is_.fotolar)
        finally:
            if os.path.exists(gecici):
                try:
                    os.remove(gecici)
                except OSError:
                    pass

    # ----- run -----------------------------------------------------------
    def baslat(self, is_: Is) -> None:
        with is_.kilit:
            if is_.durum != "uploading":
                raise Cakisma("Bu iş zaten başlatılmış.")
            if len(is_.fotolar) < dogrulama.EN_AZ_FOTO:
                raise Cakisma(f"En az {dogrulama.EN_AZ_FOTO} fotoğraf gerekli.")
            is_.durum, is_.adim, is_.mesaj = "queued", "Sırada", "Sıra bekleniyor."
        is_.kaydet()
        self._kuyruk.put(is_)

    def iptal(self, is_: Is) -> None:
        with is_.kilit:
            if is_.durum in ("uploading", "queued"):
                is_.durum, is_.adim, is_.mesaj = "cancelled", "İptal edildi", "İş iptal edildi."
            kosucu = is_.kosucu if is_.durum == "running" else None
        if kosucu is not None:
            kosucu.iptal_et()          # kills the running COLMAP process
        is_.kaydet()

    def kapat(self) -> None:
        """Program exit: stop whatever is running."""
        with self._kilit:
            isler = list(self._isler.values())
        for is_ in isler:
            if is_.durum == "running" and is_.kosucu is not None:
                is_.kosucu.iptal_et()

    def _bitir(self, is_: Is, durum: str, adim: str, mesaj: str, rapor=None, onizleme=None) -> None:
        with is_.kilit:
            is_.durum, is_.adim, is_.mesaj = durum, adim, mesaj
            is_.rapor, is_.onizleme, is_.kosucu = rapor, onizleme, None
            if durum == "done":
                is_.ilerleme = 1.0
        is_.kaydet()

    def _calis(self) -> None:
        while True:
            is_ = self._kuyruk.get()
            if is_ is None:
                return
            with is_.kilit:
                if is_.durum != "queued":
                    continue
                is_.durum, is_.adim = "running", "Hazırlık"
                is_.mesaj = f"{len(is_.fotolar)} fotoğraf işleniyor."
                is_.kosucu = Kosucu(self.ayar["colmap"], is_.klasor, os.path.join(is_.klasor, "colmap.log"))
                kosucu = is_.kosucu
            is_.kaydet()                    # is.json says "running" while it runs

            def bildir(adim: str, ilerleme: float, _is=is_) -> None:
                with _is.kilit:
                    _is.adim = adim
                    _is.ilerleme = max(_is.ilerleme, min(0.999, float(ilerleme)))   # never goes back

            try:
                boru = self._boru
                if boru is None:
                    import islem_hatti
                    boru = islem_hatti.calistir
                sonuc = boru(is_klasoru=is_.klasor, ad=is_.ad, kalite=is_.kalite, isaretler=is_.isaretler,
                             ayar=self.ayar, kosucu=kosucu, bildir=bildir, beyan_edilen=is_.foto_sayisi,
                             kirp=is_.kirp)
            except IptalEdildi:
                self._bitir(is_, "cancelled", "İptal edildi", "İş iptal edildi.")
            except ColmapHatasi as hata:
                kuyruk = "\n".join(hata.kuyruk.splitlines()[-15:])[-2000:]
                self._bitir(is_, "failed", "Hata",
                            f"COLMAP '{hata.komut}' adımında hata verdi (kod {hata.kod}).\n{kuyruk}")
            except Exception as hata:  # noqa: BLE001 - the job must end in a clear state
                gunluk.error("iş %s başarısız:\n%s", is_.kimlik, traceback.format_exc())
                mesaj = str(hata) if isinstance(hata, IslemHatasi) else \
                    f"Beklenmeyen hata ({type(hata).__name__}): {hata}"
                self._bitir(is_, "failed", "Hata", mesaj[:2000])
            else:
                self._bitir(is_, "done", "Bitti", "Model hazır.", sonuc["rapor"], sonuc["onizleme"])
