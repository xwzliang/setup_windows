@echo off
setlocal DisableDelayedExpansion
set "PSModulePath="
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp0games\Setup-Game.ps1" -DefaultAction start %*
exit /b %errorlevel%
