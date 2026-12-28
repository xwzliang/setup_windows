@echo off
setlocal DisableDelayedExpansion
"%~dp0setup.cmd" configure dotfiles -Apply %*
