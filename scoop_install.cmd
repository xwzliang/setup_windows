@echo off
setlocal DisableDelayedExpansion
set "PSModulePath="
if not defined SCOOP set "SCOOP=%USERPROFILE%\scoop"
set "PATH=%SCOOP%\shims;%PATH%"

where.exe /q scoop.cmd
if errorlevel 1 (
    powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -Command ^
        "Invoke-Expression (New-Object Net.WebClient).DownloadString('https://get.scoop.sh')" || exit /b 1
)

where.exe /q git.exe
if errorlevel 1 call scoop install git || exit /b 1

if not exist "%SCOOP%\buckets\extras" call scoop bucket add extras
if not exist "%SCOOP%\buckets\wsl" call scoop bucket add wsl https://git.irs.sh/KNOXDEV/wsl

for %%A in (sharpkeys cmder windows-terminal cygwin 7zip autohotkey make win-vind emacs) do (
    call scoop install %%A || exit /b 1
)
exit /b 0
