@echo off
setlocal DisableDelayedExpansion
if "%~1"=="" "%~dp0setup.cmd" show hostname
"%~dp0setup.cmd" configure hostname -Hostname %*
