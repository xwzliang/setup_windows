@echo off
setlocal DisableDelayedExpansion
set "PSModulePath="
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp0gta_v\Setup-GTAV.ps1" %*
exit /b %errorlevel%
