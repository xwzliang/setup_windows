@echo off
setlocal DisableDelayedExpansion
set "PSModulePath="
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp0Test-GameStartupPin.ps1"
exit /b %errorlevel%
