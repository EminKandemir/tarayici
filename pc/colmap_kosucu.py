"""Running COLMAP as a child process: argument lists only (never a shell),
output tail kept for error messages, cancellable."""
from __future__ import annotations

import collections
import os
import subprocess
import threading


class ColmapHatasi(Exception):
    def __init__(self, komut: str, kod: int, kuyruk: str):
        super().__init__(f"COLMAP {komut} hata kodu {kod}")
        self.komut, self.kod, self.kuyruk = komut, kod, kuyruk


class IptalEdildi(Exception):
    pass


class Kosucu:
    def __init__(self, colmap_exe: str, calisma_klasoru: str, gunluk_yolu: str | None = None):
        self.colmap_exe = os.path.abspath(colmap_exe)
        self.calisma_klasoru = calisma_klasoru
        self.gunluk_yolu = gunluk_yolu
        self._kilit = threading.Lock()
        self._surec: subprocess.Popen | None = None
        self.iptal = threading.Event()

    def _ortam(self) -> dict:
        """COLMAP needs its own DLL folder on PATH and the Qt plugin folder
        (what COLMAP.bat sets)."""
        ortam = dict(os.environ)
        bin_klasoru = os.path.dirname(self.colmap_exe)
        kok = os.path.dirname(bin_klasoru)
        ortam["PATH"] = bin_klasoru + os.pathsep + ortam.get("PATH", "")
        ortam["QT_PLUGIN_PATH"] = os.path.join(kok, "plugins")
        return ortam

    def iptal_et(self) -> None:
        """Request cancellation and kill the running COLMAP process, if any."""
        self.iptal.set()
        with self._kilit:
            surec = self._surec
        if surec is not None and surec.poll() is None:
            try:
                surec.kill()
            except OSError:
                pass

    def calistir(self, komut: str, argumanlar: list, satir_geldi=None) -> str:
        """Run `colmap <komut> <argumanlar...>`; returns the output tail.
        Raises ColmapHatasi on a non-zero exit code, IptalEdildi on cancel."""
        if self.iptal.is_set():
            raise IptalEdildi()
        tam = [self.colmap_exe, komut, "--log_target", "stderr", "--log_color", "0"]
        tam += [str(a) for a in argumanlar]
        kuyruk = collections.deque(maxlen=60)
        bayrak = getattr(subprocess, "CREATE_NO_WINDOW", 0)
        # line buffered: the log on disk shows where a long step is
        gunluk = open(self.gunluk_yolu, "a", encoding="utf-8", buffering=1) if self.gunluk_yolu else None
        try:
            if gunluk:
                gunluk.write("\n$ colmap " + " ".join(tam[1:]) + "\n")
            surec = subprocess.Popen(
                tam, cwd=self.calisma_klasoru, env=self._ortam(), stdin=subprocess.DEVNULL,
                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                encoding="utf-8", errors="replace", creationflags=bayrak)
            with self._kilit:
                self._surec = surec
            if self.iptal.is_set():      # cancelled while starting
                surec.kill()
            for satir in surec.stdout:
                satir = satir.rstrip()
                kuyruk.append(satir)
                if gunluk:
                    gunluk.write(satir + "\n")
                if satir_geldi is not None:
                    try:
                        satir_geldi(satir)
                    except Exception:
                        pass
            kod = surec.wait()
        finally:
            with self._kilit:
                self._surec = None
            if gunluk:
                gunluk.close()
        if self.iptal.is_set():
            raise IptalEdildi()
        if kod != 0:
            raise ColmapHatasi(komut, kod, "\n".join(kuyruk))
        return "\n".join(kuyruk)
