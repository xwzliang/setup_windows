@echo off
setlocal DisableDelayedExpansion
set "KEYMAP=%~dp0keyboard\keyboard_setup.ahk"
if /i "%~1"=="mac" set "KEYMAP=%~dp0keyboard\keyboard_setup_mac_keyboard.ahk"

set "PSModulePath="
powershell.exe -NoProfile -Command ^
    "$ErrorActionPreference = 'Stop';" ^
    "$startup = [Environment]::GetFolderPath('Startup');" ^
    "$name = [IO.Path]::GetFileName($env:KEYMAP) + '.lnk';" ^
    "$shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path $startup $name));" ^
    "$shortcut.TargetPath = $env:KEYMAP;" ^
    "$shortcut.Save()" || exit /b 1

start "" autohotkey.exe "%KEYMAP%"
