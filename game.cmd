@echo off
setlocal DisableDelayedExpansion
set "PSModulePath="
if /i "%~1"=="watch" goto run_pin
if /i "%~1"=="check" goto run_pin
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp0games\Setup-Game.ps1" -DefaultAction start %*
exit /b %errorlevel%

:run_pin
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp0game_startup_pin\GameStartupPin.ps1" %*
exit /b %errorlevel%
