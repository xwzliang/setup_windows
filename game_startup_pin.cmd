@echo off
setlocal DisableDelayedExpansion
set "PSModulePath="
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp0game_startup_pin\GameStartupPin.ps1" %*
exit /b %errorlevel%
