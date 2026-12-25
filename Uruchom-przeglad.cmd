@echo off
rem Uruchamia przeglad i otwiera raport w przegladarce. Niczego nie zmienia w systemie.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Przeglad-Komputera.ps1" %*
pause
