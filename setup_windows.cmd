@echo off
setlocal DisableDelayedExpansion
"%~dp0setup.cmd" setup workstation -Apply %*
