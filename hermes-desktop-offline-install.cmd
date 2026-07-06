@echo off
setlocal EnableExtensions
cd /d "%~dp0"
set "ARGS=%*"
if /i "%~1"=="/check" set "ARGS=-Check"
if /i "%~1"=="/no-start" set "ARGS=-NoStart"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0hermes-desktop-offline-install.ps1" %ARGS%
exit /b %ERRORLEVEL%