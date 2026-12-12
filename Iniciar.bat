@echo off
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0MnemoSync.ps1" %*
exit /b %errorlevel%
