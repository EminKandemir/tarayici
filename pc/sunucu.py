"""HTTP layer (standard library only).  See BENIOKU.md for the protocol."""
from __future__ import annotations

import hmac
import json
import logging
import os
import re
import socket
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import dogrulama
from isler import Cakisma, IsDeposu

gunluk = logging.getLogger("tarayici")
SURUM = 1
KOD_BASLIGI = "X-Tarayici-Code"
_YOL_KARAKTERLERI = re.compile(r"^[A-Za-z0-9_./-]*$")
EN_COK_BEKLEYEN_RET = 32


class _Yanit(Exception):
    """Ends the request with an error status and a Turkish message."""

    def __init__(self, kod: int, mesaj: str, kapat: bool = False):
        super().__init__(mesaj)
        self.kod, self.mesaj, self.kapat = kod, mesaj, kapat


def _sabit_reddet(_):
    raise ValueError("NaN")


class Sunucu(ThreadingHTTPServer):
    daemon_threads = True
    # On Windows SO_REUSEADDR would let another program take over the port.
    allow_reuse_address = os.name != "nt"

    def __init__(self, adres, depo: IsDeposu, kod: str):
        self.depo = depo
        self.kod_bayt = kod.encode("ascii")
        self.ad = socket.gethostname()
        self.ret_kilidi = threading.Lock()      # wrong codes are answered one per second
        self.sayac_kilidi = threading.Lock()
        self.bekleyen_ret = 0
        super().__init__(adres, Isleyici)


class Isleyici(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version = "TarayiciPC/1"
    sys_version = ""
    timeout = 120

    # ----- plumbing ------------------------------------------------------
    def log_message(self, bicim, *args):       # never logs headers (the code)
        gunluk.info("%s %s", self.client_address[0], bicim % args)

    def log_request(self, code="-", size="-"):
        # The phone asks for the job state every second: keep those quiet.
        if self.command == "GET" and str(getattr(code, "value", code)) == "200":
            return
        super().log_request(code, size)

    def _json(self, kod: int, veri: dict) -> None:
        govde = json.dumps(veri, ensure_ascii=False, allow_nan=False).encode("utf-8")
        self.send_response(kod)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(govde)))
        if self.close_connection:
            self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(govde)

    def send_error(self, code, message=None, explain=None):   # errors are JSON too
        self.close_connection = True
        try:
            self._json(code, {"error": "Geçersiz istek"})
        except OSError:
            pass

    def _yetkili(self) -> bool:
        gelen = self.headers.get(KOD_BASLIGI) or ""
        return hmac.compare_digest(gelen.encode("utf-8", "replace"), self.server.kod_bayt)

    def _reddet(self) -> None:
        """Wrong or missing code: wait a second, then 401.  The waits are
        serialised, so guessing is limited to one try per second however
        many connections are opened; excess connections are dropped."""
        self.close_connection = True
        s = self.server
        with s.sayac_kilidi:
            if s.bekleyen_ret >= EN_COK_BEKLEYEN_RET:
                return
            s.bekleyen_ret += 1
        try:
            with s.ret_kilidi:
                time.sleep(1.0)
        finally:
            with s.sayac_kilidi:
                s.bekleyen_ret -= 1
        self._json(401, {"error": "kod"})

    def _uzunluk(self, zorunlu: bool, en_cok: int) -> int:
        if self.headers.get("Transfer-Encoding"):
            raise _Yanit(411, "Content-Length gerekli", kapat=True)
        ham = self.headers.get("Content-Length")
        if ham is None:
            if zorunlu:
                raise _Yanit(411, "Content-Length gerekli", kapat=True)
            return 0
        try:
            n = int(ham)
        except ValueError:
            raise _Yanit(400, "Content-Length geçersiz", kapat=True) from None
        if n < 0:
            raise _Yanit(400, "Content-Length geçersiz", kapat=True)
        if n > en_cok:
            raise _Yanit(413, "Gönderilen veri çok büyük", kapat=True)
        return n

    def _govde(self, zorunlu: bool) -> bytes:
        n = self._uzunluk(zorunlu, dogrulama.EN_BUYUK_JSON_BAYT)
        veri = self.rfile.read(n) if n else b""
        if len(veri) != n:
            raise _Yanit(400, "İstek eksik geldi", kapat=True)
        return veri

    def _is(self, kimlik: str):
        is_ = self.server.depo.al(kimlik)
        if is_ is None:
            raise _Yanit(404, "İş bulunamadı", kapat=True)
        return is_

    # ----- routing -------------------------------------------------------
    def _isle(self, metot: str) -> None:
        if not self._yetkili():
            self._reddet()
            return
        try:
            yol = self.path.split("?", 1)[0]
            if not _YOL_KARAKTERLERI.fullmatch(yol) or ".." in yol:
                raise _Yanit(404, "Bulunamadı", kapat=True)
            p = [x for x in yol.split("/") if x]
            if metot == "GET" and p == ["ping"]:
                self._json(200, {"ok": True, "name": self.server.ad, "version": SURUM})
            elif metot == "POST" and p == ["jobs"]:
                self._is_olustur()
            elif len(p) >= 2 and p[0] == "jobs":
                is_ = self._is(p[1])
                if metot == "GET" and len(p) == 2:
                    self._json(200, is_.durum_sozlugu())
                elif metot == "GET" and p[2:] == ["model"]:
                    self._model(is_)
                elif metot == "POST" and p[2:] == ["start"]:
                    self._govde(False)
                    self.server.depo.baslat(is_)
                    self._json(200, {"ok": True})
                elif metot == "POST" and p[2:] == ["cancel"]:
                    self._govde(False)
                    self.server.depo.iptal(is_)
                    self._json(200, {"ok": True})
                elif metot == "PUT" and len(p) == 4 and p[2] == "photos":
                    self._foto(is_, p[3])
                else:
                    raise _Yanit(404, "Bulunamadı", kapat=True)
            else:
                raise _Yanit(404, "Bulunamadı", kapat=True)
        except _Yanit as y:
            self.close_connection = self.close_connection or y.kapat
            self._json(y.kod, {"error": y.mesaj})
        except dogrulama.Gecersiz as hata:
            self.close_connection = True
            self._json(400, {"error": str(hata)})
        except Cakisma as hata:
            self.close_connection = True
            self._json(409, {"error": str(hata)})
        except (ConnectionError, TimeoutError):
            self.close_connection = True
        except Exception:  # noqa: BLE001
            gunluk.exception("istek işlenemedi")
            self.close_connection = True
            try:
                self._json(500, {"error": "Sunucu hatası"})
            except OSError:
                pass

    def _is_olustur(self) -> None:
        ham = self._govde(True)
        try:
            veri = json.loads(ham.decode("utf-8"), parse_constant=_sabit_reddet)
        except (ValueError, RecursionError):
            raise _Yanit(400, "Geçersiz JSON") from None
        is_ = self.server.depo.olustur(dogrulama.is_istegini_dogrula(veri))
        self._json(200, {"id": is_.kimlik})

    def _foto(self, is_, ad: str) -> None:
        if not dogrulama.foto_adi_gecerli(ad):
            raise _Yanit(400, "Dosya adı geçersiz", kapat=True)
        n = self._uzunluk(True, dogrulama.EN_BUYUK_FOTO_BAYT)
        if n == 0:
            raise _Yanit(400, "Fotoğraf boş", kapat=True)
        sayi = self.server.depo.foto_kaydet(is_, ad, self.rfile, n)
        self._json(200, {"ok": True, "received": sayi})

    def _model(self, is_) -> None:
        with is_.kilit:
            yol = is_.onizleme if is_.durum == "done" else None
        if not yol or not os.path.isfile(yol):
            raise _Yanit(404, "Model henüz hazır değil")
        boyut = os.path.getsize(yol)
        self.send_response(200)
        self.send_header("Content-Type", "model/obj")
        self.send_header("Content-Length", str(boyut))
        self.end_headers()
        with open(yol, "rb") as f:
            while True:
                parca = f.read(1 << 16)
                if not parca:
                    break
                self.wfile.write(parca)

    def do_GET(self):
        self._isle("GET")

    def do_POST(self):
        self._isle("POST")

    def do_PUT(self):
        self._isle("PUT")
