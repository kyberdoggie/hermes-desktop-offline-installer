@echo off
setlocal EnableExtensions
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0download-npm-cache.ps1" %*
exit /b %ERRORLEVEL%
