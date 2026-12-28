@echo off
setlocal DisableDelayedExpansion
set "DOTFILES_HOME=%USERPROFILE%"
if not "%~1"=="" (
    if /i not "%~1"=="-HomeDirectory" goto usage
    if "%~2"=="" goto usage
    if not "%~3"=="" goto usage
    set "DOTFILES_HOME=%~f2"
)
set "DOTFILES=%DOTFILES_HOME%\git\dotfiles"

if not exist "%DOTFILES%\.git" (
    git clone https://github.com/xwzliang/dotfiles.git "%DOTFILES%" || exit /b 1
)
if not exist "%DOTFILES%\install.ps1" (
    echo Missing "%DOTFILES%\install.ps1" 1>&2
    exit /b 1
)

rem Let Windows PowerShell load its own modules when launched from PowerShell 7.
set "PSModulePath="
echo Using RemoteSigned for the dotfiles installer only.
echo To enable local scripts manually in a PowerShell window, run:
echo   Set-ExecutionPolicy -Scope Process -ExecutionPolicy RemoteSigned
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -Command ^
    "$ErrorActionPreference = 'Stop';" ^
    "$origin = git -C $env:DOTFILES remote get-url origin;" ^
    "if ($LASTEXITCODE -ne 0 -or $origin -notmatch '^(https://github\.com/|git@github\.com:|ssh://git@github\.com/)xwzliang/dotfiles(\.git)?/?$') { throw 'Expected xwzliang/dotfiles as the GitHub origin.' }" ^
    "$installer = Join-Path $env:DOTFILES 'install.ps1';" ^
    "& $installer -HomeDirectory $env:DOTFILES_HOME;" ^
    "$status = & $installer status -HomeDirectory $env:DOTFILES_HOME;" ^
    "$target = Join-Path $env:DOTFILES_HOME '.codex\AGENTS.md';" ^
    "if ($status -notcontains ('[OK] ' + $target)) { throw ('Verification failed for ' + $target) }" ^
    "Write-Output ('Verified ' + $target)"
exit /b %errorlevel%

:usage
echo Usage: install_dotfiles.cmd [-HomeDirectory path] 1>&2
exit /b 2
