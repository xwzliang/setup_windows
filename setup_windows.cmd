@echo off
setlocal DisableDelayedExpansion
if not defined SCOOP set "SCOOP=%USERPROFILE%\scoop"
rem Make newly installed tools available without restarting the terminal.
set "PATH=%SCOOP%\shims;%PATH%"

call "%~dp0scoop_install.cmd" || exit /b 1
call "%~dp0install_dotfiles.cmd" || exit /b 1
call "%~dp0keyboard_setup.cmd"
exit /b %errorlevel%
