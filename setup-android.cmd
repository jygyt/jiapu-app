@echo off
setlocal
powershell.exe -NoProfile -File "%~dp0build-android.ps1"
pause
