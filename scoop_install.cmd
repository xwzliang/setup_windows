@echo off
setlocal DisableDelayedExpansion
if "%~1"=="" "%~dp0setup.cmd" install workstation -Apply
"%~dp0setup.cmd" install -Apply %*
