@echo off
setlocal DisableDelayedExpansion
set "PSModulePath="
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp0Test-Setup.ps1"
exit /b %errorlevel%
