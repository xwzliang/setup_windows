@echo off
setlocal DisableDelayedExpansion
set "PSModulePath="
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp0setup_tool\Invoke-Setup.ps1" %*
exit /b %errorlevel%
