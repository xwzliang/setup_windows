@echo off
setlocal DisableDelayedExpansion
set "ACTION=%~1"
if "%ACTION%"=="" set "ACTION=install"
set "PSModulePath="
if "%~2"=="" (
    powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp0gta_v\Setup-GTAV.ps1" -Action "%ACTION%"
) else (
    powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp0gta_v\Setup-GTAV.ps1" -Action "%ACTION%" -GameDir "%~2"
)
exit /b %errorlevel%
