@echo off
rem Tarayici PC sunucusunu baslatir. Kapatmak icin Ctrl+C.
cd /d "%~dp0"
py -3.13 tarayici_pc.py %*
if errorlevel 1 pause
