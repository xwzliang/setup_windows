@echo off
rem Run from an administrator terminal.
dism.exe /Online /Enable-Feature /FeatureName:Microsoft-Windows-Subsystem-Linux /NoRestart
exit /b %errorlevel%
