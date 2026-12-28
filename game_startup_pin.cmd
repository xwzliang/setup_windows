@echo off
setlocal DisableDelayedExpansion
set "ACTION=%~1"
if "%ACTION%"=="" set "ACTION=install"
set "PSModulePath="
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp0GameStartupPin.ps1" -Action "%ACTION%"
exit /b %errorlevel%
